#if os(iOS)
import AVKit
import SwiftUI
import UIKit

/// Plays a request full screen, in the system's player (`PhonePlayer`); a
/// copy Apple's player can't play goes to VLC, if it's installed, and no
/// player shows.
struct PlaysFullScreen: ViewModifier {
    @Binding var request: PlayRequest?
    @Environment(Library.self) private var library

    func body(content: Content) -> some View {
        content.onChange(of: request) {
            guard let asked = request else { return }
            if VLC.handOff(asked) { request = nil } else { PhonePlayer.present(asked, library) { request = nil } }
        }
    }
}

/// Playing, full screen, in the system's player, presented by UIKit as
/// AVKit expects, so its own Done leaves it (embedded in a SwiftUI cover,
/// it shows one on some iOS versions and not others): black while the
/// stream warms up, paused, then its picture fading in as its sound rises;
/// leaving (Done, AVKit's swipe down, or playback's end) fades it out as it
/// goes, stopped where it is. Its curtain is a black view in the player's
/// content overlay, as the Apple TV's is (`TVPlayer`).
@MainActor
private final class PhonePlayer: NSObject, AVPlayerViewControllerDelegate {
    private let session: PlaybackSession
    private let controller = AVPlayerViewController()
    private let curtain = UIView()
    /// Once it's gone, and the page can play again.
    private let gone: () -> Void
    private var leaving = false
    /// The one shown, kept while it is.
    private static var shown: PhonePlayer?

    private init(session: PlaybackSession, gone: @escaping () -> Void) {
        self.session = session
        self.gone = gone
        super.init()
        controller.delegate = self
        controller.modalPresentationStyle = .fullScreen
        session.onGaveUp = { [weak self] in self?.leave() }
        // Its last episode played out, it leaves, rather than spinning
        // over none.
        session.onFinished = { [weak self] in self?.leave() }
    }

    /// Presents a player over whatever's frontmost, then starts it.
    static func present(_ request: PlayRequest, _ library: Library, gone: @escaping () -> Void) {
        let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        guard var top = window?.rootViewController else { return gone() }
        while let presented = top.presentedViewController { top = presented }
        let player = PhonePlayer(session: PlaybackSession(request: request, library: library), gone: gone)
        shown = player
        top.present(player.controller, animated: true) { Task { await player.start() } }
    }

    /// Once it's on screen: its curtain, down, then the video, raised once
    /// it plays.
    private func start() async {
        if let overlay = controller.contentOverlayView {
            curtain.backgroundColor = .black
            curtain.frame = overlay.bounds
            curtain.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            overlay.addSubview(curtain)
        }
        controller.player = session.player
        guard await session.begin() else { return leave() }
        raise()
    }

    private func raise() {
        session.ramp(to: 1, over: .seconds(Platform.fade))
        UIView.animate(withDuration: Platform.fade, delay: 0, options: .curveEaseIn) { self.curtain.alpha = 0 }
    }

    /// Leaves it, as playback ends or fails: the picture fades to black as
    /// the sound falls, then it goes.
    private func leave() {
        guard !leaving else { return }
        leaving = true
        session.ramp(to: 0, over: .seconds(Platform.fade))
        UIView.animate(withDuration: Platform.fade, delay: 0, options: .curveEaseOut) {
            self.curtain.alpha = 1
        } completion: { _ in
            self.controller.dismiss(animated: true, completion: self.close)
        }
    }

    /// Done, or AVKit's swipe down: the picture fades and the sound falls
    /// as it goes; called off (a swipe let go), they come back.
    func playerViewController(_ controller: AVPlayerViewController, willEndFullScreenPresentationWithAnimationCoordinator coordinator: any UIViewControllerTransitionCoordinator) {
        guard !leaving else { return }
        session.ramp(to: 0, over: .seconds(Platform.fade))
        coordinator.animate { _ in self.curtain.alpha = 1 } completion: { context in
            if context.isCancelled { self.raise() } else { self.close() }
        }
    }

    private func close() {
        session.close()
        Self.shown = nil
        gone()
    }
}
#endif
