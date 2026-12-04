// The Mac's window when small (under 600 by 400 points, down to 320 by
// 240): the player alone, as Apple Music's mini player is: the cover (or
// the transcript, opened) taking what height is left, the cover dropped
// below 60 points; the book and the chapter playing; the book's gauge and
// its time left; the chapter's slider; the controls; then speed, sleep,
// chapters, and the transcript. The library stays beneath, kept, for the
// window grown again.

#if os(macOS)
import SwiftUI

struct CompactPlayer<Transcript: View>: View {
    @Environment(Model.self) private var model
    /// The transcript, as the window shows it, for the cover's place.
    let transcript: Transcript
    @State private var cover: PlatformImage?

    /// Below this, the window's the player alone.
    static var size: CGSize { CGSize(width: 600, height: 400) }

    var body: some View {
        if let player = model.player, let p = player.playable {
            VStack(spacing: 8) {
                Group {
                    if model.showingTranscript {
                        transcript
                    } else {
                        // What height's left; dropped when it's little.
                        GeometryReader { geo in
                            if geo.size.height >= 60 {
                                // Centered in what's left (the book page's is
                                // to its top left).
                                Group {
                                    if let cover {
                                        Image(platformImage: cover)
                                            .resizable()
                                            .aspectRatio(contentMode: .fit)
                                            .clipShape(RoundedRectangle(cornerRadius: 6))
                                            .shadow(radius: 3, y: 1)
                                    } else {
                                        RoundedRectangle(cornerRadius: 6).fill(.quaternary)
                                            .aspectRatio(1, contentMode: .fit)
                                            .overlay { Image(systemName: "book.closed").font(.largeTitle).foregroundStyle(.tertiary) }
                                    }
                                }
                                .frame(width: geo.size.width, height: geo.size.height)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                    }
                }
                .frame(maxHeight: .infinity)
                .layoutPriority(-1)
                VStack(spacing: 6) {
                    BookAndChapter(player: player, playable: p, alignment: .center, spacing: 1)
                    VStack(spacing: 0) {
                        BookGauge(player: player, playable: p)
                        HStack {
                            Spacer()
                            BookTimeLeft(player: player, playable: p)
                        }
                    }
                    ChapterSlider(player: player, playable: p, inline: true)
                    HStack(spacing: 18) {
                        ControlButton(.previousChapter, player)
                        ControlButton(.back, player)
                        ControlButton(.playPause, player) { $0.font(.title2).frame(width: 28) }
                        ControlButton(.ahead, player)
                        ControlButton(.nextChapter, player)
                    }
                    .font(.title3)
                    HStack(spacing: 14) {
                        SpeedMenu(player: player)
                        SleepMenu(player: player)
                        ChaptersMenu(player: player, playable: p)
                        TranscriptButton()
                    }
                }
                .buttonStyle(.borderless)
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
            }
            .background(.background)
            .task(id: "\(p.book.key) \(model.covers?.art(p.book.key) ?? "")") { cover = await model.covers?.image(p.book.key) }
        } else {
            ContentUnavailableView("Not Playing", systemImage: "headphones", description: Text("Widen the window for your library."))
                .background(.background)
        }
    }
}
#endif
