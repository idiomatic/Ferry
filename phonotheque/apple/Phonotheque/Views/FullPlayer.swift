// The iPhone's players: the mini player along the foot (the cover, the
// book and the chapter playing, play or pause, ahead 30, the book's gauge
// along its foot), opening the full player: the cover or the transcript
// (swiped between, their dots beneath), the chapter playing as its menu, the chapter's slider,
// the book's gauge and time left, the controls in one row, then speed,
// sleep, AirPlay, and chapters; while the transcript shows, its Share at
// the top's end.

#if os(iOS)
import AVKit
import SwiftUI

struct MiniPlayer: View {
    @Environment(Model.self) private var model

    var body: some View {
        if let player = model.player, let p = player.playable {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    RowCover(covers: model.covers, key: p.book.key)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(p.book.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                        ChapterOrTrouble(player: player)
                    }
                    Spacer(minLength: 4)
                    ControlButton(.playPause, player) { $0.font(.title2).frame(width: 36, height: 36) }
                    ControlButton(.ahead, player) { $0.font(.title3).frame(width: 36, height: 36) }
                }
                .buttonStyle(.borderless)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
                .onTapGesture { model.fullPlayer = true }
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("Opens the player")
                BookGauge(player: player, playable: p, thickness: 2)
                    .allowsHitTesting(false)
            }
            .background(.bar)
        }
    }
}

struct FullPlayer: View {
    @Environment(Model.self) private var model
    @AppStorage(TranscriptText.showsConfidenceKey) private var showsConfidence = TranscriptText.showsConfidenceByDefault
    @Environment(\.dismiss) private var dismiss
    @State private var cover: PlatformImage?
    @State private var share = TranscriptShare.reading

    /// The pager's page: the cover's 0, the transcript's 1.
    private var page: Binding<Int> {
        Binding(get: { model.showingTranscript ? 1 : 0 },
                set: { page in if (page == 1) != model.showingTranscript { model.toggleTranscript() } })
    }

    var body: some View {
        if let player = model.player, let p = player.playable {
            VStack(spacing: 16) {
                HStack {
                    Button { dismiss() } label: { Image(systemName: "chevron.down").font(.title3) }
                        .accessibilityLabel("Close")
                    Spacer()
                    Text(p.book.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Spacer()
                    // The transcript's Share, while it shows; else balancing
                    // the close button, so the name centers.
                    if model.showingTranscript {
                        ShareTranscriptButton(share: share)
                    } else {
                        Image(systemName: "chevron.down").font(.title3).hidden()
                    }
                }
                .padding(.horizontal)
                // Why there's nothing to share, while the transcript shows.
                if model.showingTranscript, case .unavailable(let why) = share {
                    Text(why).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.horizontal)
                }
                // The cover or the transcript, swiped between.
                TabView(selection: page) {
                    CoverView(image: cover, name: p.book.name)
                        .padding(.horizontal, 24)
                        .tag(0)
                    Group {
                        if let t = model.transcript, let text = t.text, t.key == p.book.key {
                            VStack(spacing: 4) {
                                if !t.status.isEmpty {
                                    Text(t.status).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                                }
                                // Its status above, not by the spinner.
                                TranscriptView(text: text, player: player, showsConfidence: showsConfidence)
                                    .transcriptFade()
                                    .id(t.key)
                                    .waitingForWords(t.waiting, status: nil, progress: t.progress)
                            }
                        } else {
                            ContentUnavailableView(model.transcriptUnavailable == nil ? "Opening the Transcript…" : "No Transcript",
                                                   systemImage: "text.alignleft",
                                                   description: model.transcriptUnavailable.map { Text($0) })
                        }
                    }
                    .tag(1)
                }
                // Its dots in a row of their own beneath, as the Home
                // Screen's and Weather's are, not over the transcript's
                // foot, where the pager's own would cover its words.
                .tabViewStyle(.page(indexDisplayMode: .never))
                PageDots(count: 2, page: page)
                    .padding(.top, -8)
                VStack(spacing: 12) {
                    ChaptersMenu(player: player, playable: p, titled: true)
                        .font(.headline)
                    ChapterSlider(player: player, playable: p)
                    VStack(spacing: 2) {
                        BookGauge(player: player, playable: p)
                        HStack {
                            Spacer()
                            BookTimeLeft(player: player, playable: p)
                        }
                    }
                    HStack {
                        ControlButton(.previousChapter, player) { $0.symbolVariant(.fill) }
                        Spacer()
                        ControlButton(.back, player)
                        Spacer()
                        ControlButton(.playPause, player) { $0.font(.system(size: 44)) }
                        Spacer()
                        ControlButton(.ahead, player)
                        Spacer()
                        ControlButton(.nextChapter, player) { $0.symbolVariant(.fill) }
                    }
                    .font(.title)
                    HStack {
                        SpeedMenu(player: player)
                        Spacer()
                        SleepMenu(player: player)
                        Spacer()
                        RoutePicker().frame(width: 32, height: 32)
                        Spacer()
                        ChaptersMenu(player: player, playable: p)
                    }
                    .font(.title3)
                }
                .buttonStyle(.borderless)
                .padding(.horizontal, 24)
                .padding(.bottom, 12)
            }
            .padding(.top, 8)
            .task(id: "\(p.book.key) \(model.covers?.art(p.book.key) ?? "")") { cover = await model.covers?.image(p.book.key) }
            // Its transcript made ready to share as the transcript shows.
            .task(id: model.showingTranscript ? p.book.key : nil) {
                guard model.showingTranscript else { return }
                share = .reading
                share = await TranscriptShare.prepare(p)
            }
        }
    }
}

/// The transcript's Share Transcript: its plain text as a file, named
/// "<book> Transcript.txt"; off, while it's read or with none to share.
private struct ShareTranscriptButton: View {
    let share: TranscriptShare

    var body: some View {
        if case .ready(let file) = share {
            ShareLink(item: file) { Image(systemName: "square.and.arrow.up").font(.title3) }
                .accessibilityLabel("Share Transcript")
        } else {
            Button {} label: { Image(systemName: "square.and.arrow.up").font(.title3) }
                .disabled(true)
                .accessibilityLabel("Share Transcript")
                .accessibilityHint(share.unavailable ?? "Reading the transcript")
        }
    }
}

/// The pager's page indicator, `UIPageControl` as the pager's own is
/// (tapped or swiped through, adjustable by VoiceOver), its dots the
/// label's colors, so they read in light and dark on the plain background.
private struct PageDots: UIViewRepresentable {
    let count: Int
    @Binding var page: Int

    func makeUIView(context: Context) -> UIPageControl {
        let v = UIPageControl()
        v.currentPageIndicatorTintColor = .label
        v.pageIndicatorTintColor = .tertiaryLabel
        v.hidesForSinglePage = true
        v.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .valueChanged)
        v.setContentHuggingPriority(.required, for: .vertical)
        return v
    }

    func updateUIView(_ view: UIPageControl, context: Context) {
        context.coordinator.page = $page
        view.numberOfPages = count
        view.currentPage = page
    }

    func makeCoordinator() -> Coordinator { Coordinator(page: $page) }

    @MainActor final class Coordinator: NSObject {
        var page: Binding<Int>
        init(page: Binding<Int>) { self.page = page }
        @objc func changed(_ control: UIPageControl) { page.wrappedValue = control.currentPage }
    }
}

/// AirPlay's route picker.
private struct RoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.prioritizesVideoDevices = false
        return v
    }

    func updateUIView(_ view: AVRoutePickerView, context: Context) {}
}
#endif
