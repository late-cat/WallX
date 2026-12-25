// The desktop side: a borderless window behind the desktop icons on every screen, playing the video in a seamless
// loop with hardware decoding. It stops decoding whenever nobody can see it.
import AppKit
import AVFoundation

final class WallView: NSView {
    let playerLayer = AVPlayerLayer()
    let imageLayer = CALayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        let root = CALayer()
        root.backgroundColor = NSColor.black.cgColor
        layer = root
        for l in [imageLayer, playerLayer] {
            l.frame = bounds
            l.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
            l.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull()]
            root.addSublayer(l)
        }
        imageLayer.masksToBounds = true
    }
    required init?(coder: NSCoder) { fatalError() }
}

final class DesktopWall {
    enum Content: Equatable { case none, video(URL), image(URL) }

    private(set) var content: Content = .none
    private var fit: Fit = .fill
    private var windows: [NSWindow] = []
    private var player: AVQueuePlayer?
    private var looper: AVPlayerLooper?
    private var pauseReasons: Set<String> = []
    private var alpha: CGFloat = 1
    var onVisibilityChange: (() -> Void)?
    /// While the screen is locked the windows are not visible, but the video may be kept running to stay in step.
    var ignoreVisibility = false { didSet { setPaused(!isVisible && !ignoreVisibility, reason: "hidden") } }

    init() {
        let nc = NotificationCenter.default
        nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in self?.rebuildWindows() }
        nc.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: nil, queue: .main) { [weak self] n in
            guard let self, let w = n.object as? NSWindow, self.windows.contains(w) else { return }
            self.setPaused(!self.isVisible && !self.ignoreVisibility, reason: "hidden")
            self.onVisibilityChange?()
        }
    }

    var isVisible: Bool { windows.contains { $0.occlusionState.contains(.visible) } }
    var isPlaying: Bool { player != nil && pauseReasons.isEmpty }
    var currentTime: Double { player?.currentTime().seconds ?? 0 }

    func show(_ new: Content, fit newFit: Fit) {
        let contentChanged = new != content
        content = new; fit = newFit
        if case .none = new {
            player?.pause(); player = nil; looper = nil
            windows.forEach { $0.orderOut(nil) }; windows.removeAll()
            return
        }
        if contentChanged {
            player?.pause(); player = nil; looper = nil
            if case .video(let url) = new {
                let item = AVPlayerItem(url: url)
                item.preferredForwardBufferDuration = 1
                let q = AVQueuePlayer()
                q.isMuted = true
                q.preventsDisplaySleepDuringVideoPlayback = false    // a wallpaper must never keep the display awake
                q.allowsExternalPlayback = false
                q.automaticallyWaitsToMinimizeStalling = false
                looper = AVPlayerLooper(player: q, templateItem: item)
                player = q
            }
        }
        rebuildWindows()
        applyPlayState()
    }

    private func rebuildWindows() {
        windows.forEach { $0.orderOut(nil) }
        windows.removeAll()
        if case .none = content { return }
        for screen in NSScreen.screens {
            let w = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.setFrame(screen.frame, display: false)
            // just above the system wallpaper, below the desktop icons and widgets
            w.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)
            w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
            w.ignoresMouseEvents = true
            w.isOpaque = true
            w.backgroundColor = .black
            w.hasShadow = false
            w.isReleasedWhenClosed = false
            w.animationBehavior = .none
            w.alphaValue = alpha
            let v = WallView(frame: NSRect(origin: .zero, size: screen.frame.size))
            switch content {
            case .video:
                v.playerLayer.player = player
                v.playerLayer.videoGravity = fit.videoGravity
                v.imageLayer.isHidden = true
            case .image(let url):
                v.playerLayer.isHidden = true
                if let img = NSImage(contentsOf: url) {
                    var r = NSRect(origin: .zero, size: img.size)
                    v.imageLayer.contents = img.cgImage(forProposedRect: &r, context: nil, hints: nil)
                }
                v.imageLayer.contentsGravity = fit.contentsGravity
            case .none: break
            }
            w.contentView = v
            w.orderFrontRegardless()
            windows.append(w)
        }
    }

    func setPaused(_ paused: Bool, reason: String) {
        if paused { pauseReasons.insert(reason) } else { pauseReasons.remove(reason) }
        applyPlayState()
    }

    private func applyPlayState() {
        guard let player else { return }
        if pauseReasons.isEmpty { if player.rate == 0 { player.play() } } else if player.rate != 0 { player.pause() }
    }

    func seek(to seconds: Double, completion: @escaping () -> Void) {
        guard let player, seconds.isFinite else { completion(); return }
        player.seek(to: CMTime(seconds: max(0, seconds), preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { _ in
            DispatchQueue.main.async(execute: completion)
        }
    }

    func setAlpha(_ a: CGFloat, duration: TimeInterval = 0) {
        alpha = a
        if duration <= 0 { windows.forEach { $0.alphaValue = a }; return }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = duration
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            windows.forEach { $0.animator().alphaValue = a }
        }
    }
}
