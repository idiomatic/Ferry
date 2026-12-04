// The player bar along the window's foot, for listening by the chapter:
// the book's gauge along its top, from the title's left to the time
// left's right; the book and the chapter playing,
// in full; previous chapter, back 15, play or pause, ahead 30, and next
// chapter; the chapter's slider, its times beside it; speed, sleep,
// chapters, and the transcript; and at its end the book's time left.
// The Mac's alone (the iPhone's are FullPlayer.swift's); shown with nothing
// loaded too, its controls off, as nothing hides it. In two rows in a
// window too narrow for one.

#if os(macOS)
import SwiftUI

struct PlayerBar: View {
    @Environment(Model.self) private var model

    var body: some View {
        if let player = model.player, let p = player.playable {
            VStack(spacing: 0) {
                // From the book's title's left to the time left's right.
                BookGauge(player: player, playable: p)
                    .padding(.horizontal, 16)
                // One row where it fits; two in a narrow window (the book
                // and its time left, then the controls, the slider, and the
                // rest), so the window narrows to half a screen.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: 16) {
                        title(player, p).frame(minWidth: 120, idealWidth: 260, maxWidth: 300, alignment: .leading)
                        HStack(spacing: 14) { controls(player) }.fixedSize()
                        ChapterSlider(player: player, playable: p, inline: true).frame(minWidth: 180, idealWidth: 340, maxWidth: 340)
                        Spacer(minLength: 8)
                        HStack(spacing: 12) { trailing(player, p) }.fixedSize()
                        // At the row's end, its right the gauge's.
                        BookTimeLeft(player: player, playable: p).fixedSize()
                    }
                    VStack(spacing: 6) {
                        HStack(alignment: .firstTextBaseline) {
                            title(player, p)
                            Spacer(minLength: 8)
                            BookTimeLeft(player: player, playable: p).fixedSize()
                        }
                        HStack(alignment: .center, spacing: 12) {
                            HStack(spacing: 12) { controls(player) }.fixedSize()
                            ChapterSlider(player: player, playable: p, inline: true).frame(minWidth: 100)
                            HStack(spacing: 10) { trailing(player, p) }.fixedSize()
                        }
                    }
                }
                .buttonStyle(.borderless)
                .padding(.horizontal, 16)
                .padding(.top, 2)
                .padding(.bottom, 8)
            }
            .background(.bar)
        } else {
            idle
        }
    }

    /// Nothing loaded: the bar as it would be, its controls off, so it
    /// stays where it is and the window doesn't jump once a book loads.
    private var idle: some View {
        VStack(spacing: 0) {
            Rectangle().fill(.secondary.opacity(0.25)).frame(height: 3).padding(.vertical, 3).padding(.horizontal, 16)
            HStack(spacing: 16) {
                VStack(alignment: .leading) {
                    Text("Not Playing").font(.headline).foregroundStyle(.secondary)
                    Text(" ").font(.caption)
                }
                .frame(minWidth: 120, idealWidth: 260, maxWidth: 300, alignment: .leading)
                HStack(spacing: 14) {
                    ForEach(["backward.end", "gobackward.15", "play.fill", "goforward.30", "forward.end"], id: \.self) {
                        Image(systemName: $0)
                    }
                }
                Slider(value: .constant(0), in: 0...1).controlSize(.small).frame(minWidth: 80, idealWidth: 340, maxWidth: 340).disabled(true)
                Spacer()
            }
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 16)
            .padding(.top, 2)
            .padding(.bottom, 8)
        }
        .background(.bar)
    }

    /// The book and the chapter playing, showing the book's page.
    private func title(_ player: Player, _ p: Playable) -> some View {
        Button { model.showPlaying() } label: {
            BookAndChapter(player: player, playable: p)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func controls(_ player: Player) -> some View {
        ControlButton(.previousChapter, player)
        ControlButton(.back, player)
        ControlButton(.playPause, player) { $0.frame(width: 20) }
        ControlButton(.ahead, player)
        ControlButton(.nextChapter, player)
            .disabled(player.chapterIndex.map { $0 + 1 >= (player.playable?.chapters.count ?? 0) } ?? true)
    }

    /// Speed, sleep, chapters, and the transcript.
    @ViewBuilder
    private func trailing(_ player: Player, _ p: Playable) -> some View {
        SpeedMenu(player: player)
        SleepMenu(player: player)
        ChaptersMenu(player: player, playable: p)
        TranscriptButton()
    }
}
#endif
